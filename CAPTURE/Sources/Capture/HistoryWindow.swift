import AppKit
import CaptureCore
import UniformTypeIdentifiers

/// Everything captured, newest first, with search.
final class HistoryWindow: UtilityPanel, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private enum Row {
        case day(Date)
        case capture(Capture)
    }

    private let store: Store
    private let onSettings: () -> Void

    private var captures: [Capture] = []
    /// Folded text by capture, prepared once so that typing in search stays immediate.
    private var folded: [String: String] = [:]
    private var rows: [Row] = []
    private var heights: [String: CGFloat] = [:]
    private var heightsWidth: CGFloat = 0
    private var deleted: [Capture] = []

    private var editing: String?
    private let editorScroll: NSScrollView
    private let editor: WritingView

    private let table = HistoryTable()
    private let scroll = NSScrollView()
    private let search = SearchField()
    private let empty = Style.label()
    private let message = Style.label(color: Style.text)
    private var filter = Filter.all
    private lazy var filterButton = TextButton("") { [unowned self] in chooseFilter($0) }
    private lazy var rangeLine = RangeLine(
        onChange: { [unowned self] in countRange() },
        onExport: { [unowned self] in chooseRangeExport($0) },
        onLeave: { [unowned self] in closeRange() })
    private lazy var undoButton = TextButton("Undo") { [unowned self] _ in undoOutsideText() }
    private let ruler = CaptureRow.contentLabel()

    init(store: Store, onSettings: @escaping () -> Void) {
        self.store = store
        self.onSettings = onSettings
        (editorScroll, editor) = WritingView.make(font: Style.body)
        super.init(size: NSSize(width: 700, height: 720), style: [.closable, .resizable])
        title = "CAPTURE History"
        contentMinSize = NSSize(width: 480, height: 320)
        build()
    }

    // MARK: Layout

    private func build() {
        let name = Style.name(size: 11)
        let settings = TextButton("Settings") { [unowned self] _ in onSettings() }
        let export = TextButton("Export") { [unowned self] in chooseExport($0) }
        let searchLine = Hairline()
        undoButton.emphasised = true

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

        let column = NSTableColumn(identifier: .init("capture"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = Style.background
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.focusRingType = .none
        table.allowsMultipleSelection = false
        table.setAccessibilityLabel("Captures")
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(editClicked)
        table.onKey = { [unowned self] in key($0) }
        table.menu = rowMenu()

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        empty.alignment = .center

        editor.onKeep = { [unowned self] in finishEditing(keep: true) }
        editor.onLeave = { [unowned self] in finishEditing(keep: false) }
        editor.onChange = { [unowned self] in fitEditor() }
        editor.setAccessibilityLabel("Edit capture")

        let content = TopView()
        [name, settings, export, search, filterButton, searchLine, scroll, empty, message, undoButton, rangeLine].forEach(content.addSubview)
        content.onLayout = { [unowned self] b in
            name.frame = NSRect(x: 34, y: 8, width: 120, height: 15)
            let s = settings.intrinsicContentSize.width, e = export.intrinsicContentSize.width
            settings.frame = NSRect(x: b.width - 28 - s, y: 5, width: s, height: 20)
            export.frame = NSRect(x: settings.frame.minX - 22 - e, y: 5, width: e, height: 20)
            let f = filterButton.intrinsicContentSize.width
            filterButton.frame = NSRect(x: b.width - 28 - f, y: 47, width: f, height: 20)
            search.frame = NSRect(x: 26, y: 48, width: filterButton.frame.minX - 16 - 26, height: 20)
            searchLine.frame = NSRect(x: 28, y: 76, width: b.width - 56, height: 1)
            let footer: CGFloat = message.stringValue.isEmpty && rangeLine.isHidden ? 0 : 38
            scroll.frame = NSRect(x: 0, y: 77, width: b.width, height: b.height - 77 - footer)
            empty.frame = NSRect(x: 28, y: 77 + (b.height - 77) * 0.4, width: b.width - 56, height: 20)
            let u = undoButton.intrinsicContentSize.width
            undoButton.frame = NSRect(x: b.width - 28 - u, y: b.height - 29, width: u, height: 20)
            let edge = undoButton.isHidden ? b.width - 28 : undoButton.frame.minX - 12
            message.frame = NSRect(x: 26, y: b.height - 28, width: edge - 28, height: 18)
            rangeLine.frame = NSRect(x: 0, y: b.height - 38, width: b.width, height: 38)
        }
        contentView = content
        rangeLine.isHidden = true
        setFilter(.all)
        say("")
    }

    private func rowMenu() -> NSMenu {
        let menu = NSMenu()
        for (title, action) in [("Copy", #selector(copyClicked)), ("Edit", #selector(editClicked)), ("Delete", #selector(deleteClicked))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        return menu
    }

    /// One quiet line at the bottom, only when there is something to say.
    private func say(_ text: String, undo: Bool = false) {
        if !text.isEmpty { closeRange() }
        message.stringValue = text
        undoButton.isHidden = !undo
        contentView?.needsLayout = true
    }

    private func sayBriefly(_ text: String) {
        say(text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.message.stringValue == text { self?.say("") }
        }
    }

    // MARK: Opening

    func toggle() {
        if isVisible && isKeyWindow { dismiss() } else { open() }
    }

    func open() {
        if !isVisible, let area = Self.mouseScreen?.visibleFrame {
            let size = NSSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
            setFrame(NSRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(),
                            width: size.width, height: size.height), display: false)
            contentView?.layoutSubtreeIfNeeded()
            search.stringValue = ""
            setFilter(.all)
            load()
            scroll.contentView.scroll(to: .zero)
        }
        present()
        if editing == nil { makeFirstResponder(search) }
    }

    override func dismiss() {
        finishEditing(keep: true)
        deleted = []
        say("")
        closeRange()
        super.dismiss()
        captures = []
        folded = [:]
        show()
    }

    /// Something was captured or restored while the window may be open.
    func refresh() {
        guard isVisible else { return }
        finishEditing(keep: true)
        load()
    }

    private func load() {
        do {
            captures = try store.all()
            folded = Dictionary(uniqueKeysWithValues: captures.map { ($0.id, History.folded($0.content)) })
            heights = [:]
        } catch {
            say("Could not read captures: \(error.localizedDescription)")
        }
        show()
    }

    private func show() {
        let selected = selectedCapture?.id
        let query = search.stringValue
        let found = captures.filter { filter.includes($0) && History.matches(folded[$0.id] ?? "", query: query) }
        rows = History.days(found).flatMap { [Row.day($0.date)] + $0.captures.map(Row.capture) }
        table.reloadData()
        if let selected { select(selected) }
        empty.stringValue = !rows.isEmpty ? "" : captures.isEmpty ? "Nothing captured yet"
            : query.isEmpty && filter != .all ? "Nothing \(filter.name.lowercased())" : "Nothing found"
        if !rangeLine.isHidden { countRange() }
    }

    // MARK: Filter

    private func chooseFilter(_ button: NSButton) {
        let menu = NSMenu()
        for f in Filter.allCases {
            let item = menu.addItem(withTitle: f.name, action: #selector(filterChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = f.rawValue
            item.state = f == filter ? .on : .off
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button)
    }

    @objc private func filterChosen(_ sender: NSMenuItem) {
        finishEditing(keep: true)
        setFilter(Filter(rawValue: sender.tag) ?? .all)
        show()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    private func setFilter(_ f: Filter) {
        filter = f
        filterButton.title = f.name
        filterButton.emphasised = f != .all
        filterButton.setAccessibilityLabel("Show: \(f.name)")
        contentView?.needsLayout = true
    }

    func controlTextDidChange(_ notification: Notification) {
        finishEditing(keep: true)
        show()
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(moveDown(_:)), #selector(insertNewline(_:)), #selector(insertTab(_:)):
            guard rows.count > 1 else { return true }
            if table.selectedRow < 0 { table.selectRowIndexes([1], byExtendingSelection: false) }
            table.scrollRowToVisible(table.selectedRow)
            makeFirstResponder(table)
        case #selector(cancelOperation(_:)):
            if search.stringValue.isEmpty { dismiss() } else {
                search.stringValue = ""
                show()
            }
        default: return false
        }
        return true
    }

    @objc func findCapture(_ sender: Any?) {
        finishEditing(keep: true)
        makeFirstResponder(search)
    }

    // MARK: Rows

    private func capture(at row: Int) -> Capture? {
        guard rows.indices.contains(row), case let .capture(c) = rows[row] else { return nil }
        return c
    }
    private var selectedCapture: Capture? { capture(at: table.selectedRow) }
    private func row(of id: String) -> Int? { rows.firstIndex { if case let .capture(c) = $0 { return c.id == id } else { return false } } }
    private func select(_ id: String) {
        if let r = row(of: id) { table.selectRowIndexes([r], byExtendingSelection: false) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let c = capture(at: row) else { return row == 0 ? 46 : 58 }
        let width = CaptureRow.contentWidth(in: table.bounds.width)
        if editing == c.id { return editorHeight + CaptureRow.padding * 2 }
        if width != heightsWidth { heights = [:]; heightsWidth = width }
        if let h = heights[c.id] { return h }
        ruler.stringValue = CaptureRow.shown(c.content)
        let h = ceil(ruler.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height) + CaptureRow.padding * 2
        heights[c.id] = h
        return h
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let c = capture(at: row) else {
            guard case let .day(date) = rows[row] else { return nil }
            let view = TopView()
            let label = Style.label(Format.day(date))
            view.addSubview(label)
            view.onLayout = { b in label.frame = NSRect(x: 26, y: b.height - 26, width: b.width - 56, height: 18) }
            return view
        }
        let id = NSUserInterfaceItemIdentifier("row")
        let view = tableView.makeView(withIdentifier: id, owner: nil) as? CaptureRow ?? CaptureRow(id)
        view.onCopy = { [unowned self] in copy(c) }
        view.onEdit = { [unowned self] in edit(c.id) }
        view.onDelete = { [unowned self] in delete(c) }
        view.onComplete = { [unowned self] in toggleCompleted(c.id) }
        view.set(c, editor: editing == c.id ? editorScroll : nil)
        return view
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { HistoryRowView() }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { capture(at: row) != nil }
    func tableViewSelectionDidChange(_ notification: Notification) {
        table.enumerateAvailableRowViews { view, row in
            (view.view(atColumn: 0) as? CaptureRow)?.isSelected = table.selectedRow == row
        }
    }
    func tableViewColumnDidResize(_ notification: Notification) {
        guard !rows.isEmpty else { return }
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0
            table.noteHeightOfRows(withIndexesChanged: IndexSet(rows.indices))
        }
    }

    private func key(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch event.keyCode {
        case 36, 76: selectedCapture.map { edit($0.id) }
        case 49: selectedCapture.map { toggleCompleted($0.id) }
        case 51, 117: selectedCapture.map(delete)
        case 53: dismiss()
        case 126 where table.selectedRow <= 1: makeFirstResponder(search)
        default: return false
        }
        return true
    }

    // MARK: Copy, edit, delete

    private var clicked: Capture? { capture(at: table.clickedRow) ?? selectedCapture }
    @objc private func copyClicked() { clicked.map(copy) }
    @objc private func editClicked() { clicked.map { edit($0.id) } }
    @objc private func deleteClicked() { clicked.map(delete) }

    /// Command-C with a row selected; text being edited handles its own.
    @objc func copy(_ sender: Any?) { selectedCapture.map(copy) }

    private func copy(_ c: Capture) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(c.content, forType: .string)
        sayBriefly("Copied")
    }

    /// Changes the row where it is. Under a filter it stays until the list is
    /// next drawn up, so that a slip can be reversed with a second click.
    private func toggleCompleted(_ id: String) {
        guard let i = captures.firstIndex(where: { $0.id == id }) else { return }
        let moment = captures[i].completed == nil ? Date().millis : nil
        do { try store.setCompleted(id, at: moment) } catch { return say("Not saved: \(error.localizedDescription)") }
        captures[i].completed = moment
        guard let r = row(of: id) else { return }
        rows[r] = .capture(captures[i])
        (table.view(atColumn: 0, row: r, makeIfNecessary: false) as? CaptureRow)?.show(captures[i])
    }

    private func edit(_ id: String) {
        guard editing != id else { return }
        finishEditing(keep: true)
        guard let r = row(of: id), let c = capture(at: r) else { return }
        editing = id
        editorScroll.frame.size.width = CaptureRow.contentWidth(in: table.bounds.width)
        editor.start(with: c.content)
        reload(r)
        select(id)
        table.scrollRowToVisible(r)
        makeFirstResponder(editor)
    }

    private var editorHeight: CGFloat { min(max(editor.textHeight, 17), 360) }

    private func fitEditor() {
        guard let editing, let r = row(of: editing), table.rect(ofRow: r).height != editorHeight + CaptureRow.padding * 2 else { return }
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0
            table.noteHeightOfRows(withIndexesChanged: [r])
        }
        editor.scrollRangeToVisible(editor.selectedRange())
    }

    /// Emptied text is left as it was: deleting is a separate, explicit act.
    private func finishEditing(keep: Bool) {
        guard let id = editing else { return }
        if keep {
            do {
                try store.edit(id, editor.string)
            } catch {
                say("Not saved: \(error.localizedDescription)")
                return
            }
        }
        editing = nil
        let hadKeyboard = firstResponder === editor
        editorScroll.removeFromSuperview()
        load()
        select(id)
        if hadKeyboard { makeFirstResponder(table) }
    }

    private func reload(_ r: Int) {
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0
            table.noteHeightOfRows(withIndexesChanged: [r])
        }
        table.reloadData(forRowIndexes: [r], columnIndexes: [0])
    }

    private func delete(_ c: Capture) {
        finishEditing(keep: true)
        guard let c = captures.first(where: { $0.id == c.id }) else { return }
        let r = row(of: c.id) ?? 1
        do { try store.delete(c.id) } catch { return say("Not deleted: \(error.localizedDescription)") }
        deleted.append(c)
        load()
        if let next = [r, r + 1, r - 1, r - 2].first(where: { capture(at: $0) != nil }) {
            table.selectRowIndexes([next], byExtendingSelection: false)
        }
        makeFirstResponder(table)
        say("Deleted", undo: true)
    }

    /// Brings back deletions, last first, for as long as the window is open.
    override func undoOutsideText() {
        guard let c = deleted.last else { return }
        do { try store.insert(c) } catch { return say("Not restored: \(error.localizedDescription)") }
        deleted.removeLast()
        load()
        select(c.id)
        if let r = row(of: c.id) { table.scrollRowToVisible(r) }
        makeFirstResponder(table)
        say(deleted.isEmpty ? "" : "Deleted", undo: !deleted.isEmpty)
    }

    // MARK: Export

    /// What an item of the export menu does, and to which captures. The moment is
    /// fixed when the menu opens, so that midnight cannot come between the count
    /// shown and what is copied.
    private final class Choice {
        let period: Period, now: Date, run: (Period, Date) -> Void
        init(_ period: Period, _ now: Date, _ run: @escaping (Period, Date) -> Void) {
            (self.period, self.now, self.run) = (period, now, run)
        }
    }
    @objc private func chosen(_ sender: NSMenuItem) {
        guard let c = sender.representedObject as? Choice else { return }
        c.run(c.period, c.now)
    }

    /// Whatever the search and the filter show: only the dates count.
    private func chooseExport(_ button: NSButton) {
        finishEditing(keep: true)
        let menu = NSMenu(), now = Date()
        menu.autoenablesItems = false
        for (title, period) in [("Today", Period.today), ("Yesterday", .yesterday), ("Last 7 Days", .last7Days), ("Last 30 Days", .last30Days)] {
            add(title, period, now, to: menu)
        }
        menu.addItem(withTitle: "Custom Dates…", action: #selector(openRange), keyEquivalent: "").target = self
        menu.addItem(.separator())
        add("All Captures", .all, now, to: menu)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button)
    }

    private func add(_ title: String, _ period: Period, _ now: Date, to menu: NSMenu) {
        let count = period.select(captures, now: now).count
        let item = menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
        let text = NSMutableAttributedString(string: title, attributes: [.font: NSFont.menuFont(ofSize: 0)])
        text.append(NSAttributedString(string: "   \(count)", attributes: [
            .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        item.attributedTitle = text
        item.isEnabled = count > 0
        if count > 0 { item.submenu = actions(for: period, now) }
    }

    private func actions(for period: Period, _ now: Date) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ run: @escaping (Period, Date) -> Void) {
            let item = menu.addItem(withTitle: title, action: #selector(chosen(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = Choice(period, now, run)
        }
        add("Copy as Bullet List") { [unowned self] in copy($0, $1) { Export.bullets($0) } }
        add("Copy with Timestamps") { [unowned self] in copy($0, $1) { Export.timestamped($0) } }
        add("Copy as Checklist") { [unowned self] in copy($0, $1) { Export.checklist($0) } }
        menu.addItem(.separator())
        add("Export as Markdown…") { [unowned self] in export($0, $1, "md") { Export.markdown($0) } }
        add("Export as Plain Text…") { [unowned self] in export($0, $1, "txt") { Export.plainText($0) } }
        add("Export as Checklist…") { [unowned self] in export($0, $1, "md", " checklist") { Export.checklist($0) + "\n" } }
        return menu
    }

    private func count(_ n: Int) -> String { n == 1 ? "1 capture" : "\(n) captures" }

    /// From memory to the clipboard: nothing is read from or written to disk.
    private func copy(_ period: Period, _ now: Date, as format: ([Capture]) -> String) {
        let chosen = period.select(captures, now: now)
        guard !chosen.isEmpty else { return }
        NSPasteboard.general.clearContents()
        let copied = NSPasteboard.general.setString(format(chosen), forType: .string)
        sayBriefly(copied ? "Copied \(count(chosen.count))" : "Not copied")
    }

    private func export(_ period: Period, _ now: Date, _ type: String, _ suffix: String = "", as format: @escaping ([Capture]) -> String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "CAPTURE \(Format.fileDate(now))"
        if let r = period.range(now: now) {
            let first = Format.fileDate(r.lowerBound), last = Format.fileDate(r.upperBound.addingTimeInterval(-1))
            panel.nameFieldStringValue = "CAPTURE \(first) " + (first == last ? "only" : "to \(last)")
        }
        panel.nameFieldStringValue += suffix
        panel.allowedContentTypes = [UTType(filenameExtension: type) ?? .plainText]
        NSApp.activate(ignoringOtherApps: true)
        panel.beginSheetModal(for: self) { [unowned self] response in
            guard response == .OK, let url = panel.url else { return }
            do {
                let chosen = period.select(try store.all(), now: now)
                try Data(format(chosen).utf8).write(to: url, options: .atomic)
                say("Exported \(count(chosen.count))")
            } catch {
                say("Not exported: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Custom dates

    @objc private func openRange() {
        say("")
        rangeLine.isHidden = false
        countRange()
        contentView?.needsLayout = true
        makeFirstResponder(rangeLine.first)
    }

    private func closeRange() {
        guard !rangeLine.isHidden else { return }
        let hadKeyboard = rangeLine.hasKeyboard
        rangeLine.isHidden = true
        contentView?.needsLayout = true
        if hadKeyboard { makeFirstResponder(search) }
    }

    private func countRange() {
        let n = rangeLine.period.select(captures).count
        rangeLine.show(n == 0 ? "No captures" : count(n), any: n > 0)
    }

    private func chooseRangeExport(_ button: NSButton) {
        finishEditing(keep: true)
        countRange()
        guard button.isEnabled else { return }
        actions(for: rangeLine.period, Date()).popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button)
    }
}

/// Two dates and how many captures lie between them, in the line at the bottom.
final class RangeLine: TopView {
    private final class DateField: NSDatePicker {
        var onReturn = {}, onLeave = {}
        override func keyDown(with event: NSEvent) {
            switch event.keyCode {
            case 36, 76: onReturn()
            case 53: onLeave()
            default: super.keyDown(with: event)
            }
        }
    }

    private let from = DateField(), to = DateField()
    private let dash = Style.label("–")
    private let count = Style.label()
    private let export: TextButton
    private let cancel: TextButton
    private let onChange: () -> Void

    var first: NSView { from }
    var period: Period { .custom(from.dateValue, to.dateValue) }
    var hasKeyboard: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) == true }

    init(onChange: @escaping () -> Void, onExport: @escaping (TextButton) -> Void, onLeave: @escaping () -> Void) {
        self.onChange = onChange
        export = TextButton("Export", onPress: onExport)
        cancel = TextButton("Cancel") { _ in onLeave() }
        super.init(frame: .zero)
        export.setAccessibilityLabel("Export these dates")
        for (field, name) in [(from, "From"), (to, "To")] {
            field.datePickerStyle = .textField
            field.datePickerElements = .yearMonthDay
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.font = Style.small
            field.textColor = Style.text
            field.dateValue = Date()
            field.target = self
            field.action = #selector(changed)
            field.onReturn = { [unowned self] in onExport(export) }
            field.onLeave = onLeave
            field.setAccessibilityLabel(name)
        }
        from.nextKeyView = to
        to.nextKeyView = from
        [from, dash, to, count, export, cancel].forEach(addSubview)
        onLayout = { [unowned self] b in
            var x: CGFloat = 26
            for (view, gap) in [(from, 6), (dash, 6), (to, 16)] as [(NSControl, CGFloat)] {
                let size = view.intrinsicContentSize
                view.frame = NSRect(x: x, y: 10 + ((18 - size.height) / 2).rounded() + (view === dash ? 0 : 1), width: ceil(size.width), height: size.height)
                x = view.frame.maxX + gap
            }
            let c = cancel.intrinsicContentSize.width, e = export.intrinsicContentSize.width
            cancel.frame = NSRect(x: b.width - 28 - c, y: 9, width: c, height: 20)
            export.frame = NSRect(x: cancel.frame.minX - 18 - e, y: 9, width: e, height: 20)
            count.frame = NSRect(x: x, y: 10, width: max(export.frame.minX - 12 - x, 0), height: 18)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func changed() { onChange() }

    func show(_ text: String, any: Bool) {
        count.stringValue = text
        export.isEnabled = any
        export.emphasised = any
    }
}

private extension Filter {
    var name: String {
        switch self {
        case .all: return "All"
        case .unchecked: return "Unchecked"
        case .completed: return "Completed"
        }
    }
}

/// Without the system's accent colour.
final class SearchField: NSTextField {
    override func becomeFirstResponder() -> Bool {
        defer {
            let editor = currentEditor() as? NSTextView
            editor?.insertionPointColor = Style.text
            editor?.selectedTextAttributes = [.backgroundColor: Style.selection]
        }
        return super.becomeFirstResponder()
    }
}

final class HistoryTable: NSTableView {
    var onKey: (NSEvent) -> Bool = { _ in false }
    override func keyDown(with event: NSEvent) {
        if !onKey(event) { super.keyDown(with: event) }
    }
}

final class HistoryRowView: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    override func drawSelection(in dirtyRect: NSRect) {
        Style.selected.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 14, dy: 1), xRadius: 6, yRadius: 6).fill()
    }
}

/// A small square, ticked or not.
final class CheckBox: NSButton {
    private let onPress: () -> Void
    private var hovered = false { didSet { needsDisplay = true } }

    init(onPress: @escaping () -> Void) {
        self.onPress = onPress
        super.init(frame: .zero)
        setButtonType(.switch)
        title = ""
        focusRingType = .none
        // The keyboard stays with the list, where Space does the same.
        refusesFirstResponder = true
        target = self
        action = #selector(press)
        setAccessibilityLabel("Completed")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func press() { onPress() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSRect(x: bounds.midX - 5.5, y: bounds.midY - 5.5, width: 11, height: 11)
        (hovered || isHighlighted ? Style.muted : Style.strongLine).setStroke()
        NSBezierPath(roundedRect: box, xRadius: 2.5, yRadius: 2.5).stroke()
        guard state == .on else { return }
        let tick = NSBezierPath()
        tick.move(to: NSPoint(x: box.minX + 2.8, y: box.minY + 5.8))
        tick.line(to: NSPoint(x: box.minX + 4.7, y: box.minY + 7.8))
        tick.line(to: NSPoint(x: box.minX + 8.3, y: box.minY + 3.4))
        tick.lineWidth = 1.2
        tick.lineCapStyle = .round
        tick.lineJoinStyle = .round
        Style.muted.setStroke()
        tick.stroke()
    }
}

/// Time, text, and what can be done with it.
final class CaptureRow: NSView {
    static let padding: CGFloat = 9
    private static let left: CGFloat = 122, right: CGFloat = 156

    static func contentWidth(in width: CGFloat) -> CGFloat { max(width - left - right, 80) }

    /// Very long captures are shown in part, and in full when edited.
    static func shown(_ text: String) -> String { text.utf16.count > 4000 ? text.prefix(4000) + "…" : text }

    static func contentLabel() -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: "")
        l.font = Style.body
        l.textColor = Style.text
        l.isSelectable = false
        l.maximumNumberOfLines = 20
        l.cell?.truncatesLastVisibleLine = true
        return l
    }

    var onCopy = {}, onEdit = {}, onDelete = {}, onComplete = {}
    var isSelected = false { didSet { showActions() } }
    private var hovered = false { didSet { showActions() } }

    private let time = Style.label(font: Style.mono)
    private let content = CaptureRow.contentLabel()
    private lazy var actions = [
        TextButton("Copy") { [unowned self] _ in onCopy() },
        TextButton("Edit") { [unowned self] _ in onEdit() },
        TextButton("Delete") { [unowned self] _ in onDelete() },
    ]
    private lazy var check = CheckBox { [unowned self] in onComplete() }
    private var editor: NSView?

    override var isFlipped: Bool { true }

    init(_ id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        ([time, check, content] + actions).forEach(addSubview)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        showActions()
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ c: Capture, editor: NSView?) {
        let created = Date(millis: c.created)
        time.stringValue = Format.time(created)
        time.toolTip = c.isEdited
            ? "Edited \(Format.day(Date(millis: c.modified))), \(Format.time(Date(millis: c.modified)))" : nil
        show(c)
        content.isHidden = editor != nil
        if let old = self.editor, old !== editor, old.superview === self { old.removeFromSuperview() }
        self.editor = editor
        if let editor { addSubview(editor) }
        hovered = false
        needsLayout = true
    }

    /// The text and its checkbox, without disturbing the rest of the row.
    func show(_ c: Capture) {
        let text = CaptureRow.shown(c.content)
        check.state = c.completed == nil ? .off : .on
        check.toolTip = c.completed.map { "Completed \(Format.day(Date(millis: $0))), \(Format.time(Date(millis: $0)))" }
        if c.completed == nil {
            content.stringValue = text
        } else {
            content.attributedStringValue = NSAttributedString(string: text, attributes: [
                .font: Style.body, .foregroundColor: Style.muted,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: Style.strike,
            ])
        }
    }

    private func showActions() {
        for b in actions { b.isHidden = editor != nil || !(hovered || isSelected) }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        isSelected = (superview as? NSTableRowView)?.isSelected ?? false
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func layout() {
        super.layout()
        let width = Self.contentWidth(in: bounds.width)
        time.frame = NSRect(x: 26, y: Self.padding + 1, width: 76, height: 16)
        check.frame = NSRect(x: 90, y: Self.padding - 3, width: 24, height: 24)
        // A text field draws two points in from its sides.
        content.frame = NSRect(x: Self.left - 2, y: Self.padding, width: width, height: bounds.height - Self.padding * 2)
        editor?.frame = NSRect(x: Self.left, y: Self.padding, width: width, height: bounds.height - Self.padding * 2)
        var x = bounds.width - 28
        for b in actions.reversed() {
            let w = b.intrinsicContentSize.width
            x -= w
            b.frame = NSRect(x: x, y: Self.padding - 1, width: w, height: 20)
            x -= 12
        }
    }
}
