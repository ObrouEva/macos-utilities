import AppKit
import SortCore
import SwiftUI

/// Opens the tree of folders. Choosing one only changes the plan.
struct FolderButton<Label: View>: View {
    @ObservedObject var model: Model
    let current: String?
    /// Folders worth offering first.
    var suggested: [String] = []
    let onPick: (String) -> Void
    @ViewBuilder let label: () -> Label
    @State private var open = false
    var body: some View {
        Button { open = true } label: { label() }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                FolderPicker(folders: Folders(home: model.home, protected: model.book.protected), current: current,
                             suggested: suggested, recent: model.recentFolders) { path in
                    open = false
                    // The row may move, so the popover has to be gone first.
                    DispatchQueue.main.async { onPick(path) }
                } other: {
                    open = false
                    DispatchQueue.main.async { model.pickFolder(from: current) { onPick($0) } }
                }
                .environment(\.colorScheme, .dark)
            }
    }
}

struct FolderPicker: View {
    let folders: Folders, current: String?, suggested: [String], recent: [String]
    let pick: (String) -> Void, other: () -> Void
    @State private var text = ""
    /// Every folder, once the first search has gathered them.
    @State private var all: [Folder]?
    @State private var focusTree = 0
    @FocusState private var searching: Bool

    var body: some View {
        let query = text.trimmingCharacters(in: .whitespaces)
        let results = query.isEmpty ? nil : all.map { Folders.search(query, in: $0) }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundColor(Style.muted).accessibilityHidden(true)
                TextField("Search folders", text: $text).textFieldStyle(.plain).font(.system(size: 13)).foregroundColor(Style.text)
                    .focused($searching).onSubmit { focusTree += 1 }.accessibilityLabel("Search folders")
            }
            .padding(.horizontal, 8).frame(height: 28).background(RoundedRectangle(cornerRadius: 6).fill(Style.raised))
            .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8)
            Text(current.map { "Now ↳ \(Home.spoken($0))" } ?? "Now: stays where it is").quiet(12).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 14).padding(.bottom, 8).accessibilityIdentifier("current")
            Hairline()
            ZStack {
                FolderTree(folders: folders, current: current, suggested: suggested, recent: recent, results: results, focus: focusTree, pick: pick)
                if !query.isEmpty, results?.isEmpty != false { Text(all == nil ? "Searching…" : "No folder found").quiet() }
            }
            Hairline()
            Button("New or other folder…", action: other).buttonStyle(Quiet()).padding(.horizontal, 14).frame(height: 36)
        }
        .frame(width: 360, height: 400).background(Style.background)
        .onAppear { searching = true }
        .task(id: query.isEmpty) {
            guard !query.isEmpty, all == nil else { return }
            let folders = folders
            let work = Task.detached(priority: .userInitiated) { folders.all { Task.isCancelled } }
            all = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        }
    }
}

// MARK: - The tree

private final class Node: NSObject {
    enum Kind { case title(String), folder(Folder, whole: Bool) }
    let kind: Kind
    private let load: () -> [Node]
    private(set) lazy var children = load()
    init(_ kind: Kind, _ load: @escaping () -> [Node] = { [] }) { self.kind = kind; self.load = load }
    var folder: Folder? { if case .folder(let f, _) = kind { return f } else { return nil } }
    /// A place in the tree, rather than a shortcut to one.
    var isPlace: Bool { if case .folder(_, let whole) = kind { return !whole } else { return false } }
}

private final class Outline: NSOutlineView {
    var onChoose: (Int) -> Void = { _ in }
    override func keyDown(with event: NSEvent) {
        if [36, 76, 49].contains(event.keyCode) { onChoose(selectedRow) } else { super.keyDown(with: event) }
    }
}
private final class Row: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor(Style.raised).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: 5, yRadius: 5).fill()
    }
}
private final class Cell: NSTableCellView {
    var onPress: () -> Void = {}
    override func accessibilityPerformPress() -> Bool {
        onPress()
        return true
    }
}

private struct FolderTree: NSViewRepresentable {
    let folders: Folders, current: String?, suggested: [String], recent: [String], results: [Folder]?, focus: Int
    let pick: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let outline = Outline(), scroll = NSScrollView(), column = NSTableColumn(identifier: .init("folder"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .plain
        outline.backgroundColor = .clear
        outline.rowHeight = 26
        outline.indentationPerLevel = 14
        outline.intercellSpacing = .zero
        outline.focusRingType = .none
        outline.setAccessibilityLabel("Folders")
        outline.dataSource = context.coordinator
        outline.delegate = context.coordinator
        outline.target = context.coordinator
        outline.action = #selector(Coordinator.click)
        outline.onChoose = { [weak c = context.coordinator] in c?.choose($0) }
        scroll.documentView = outline
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.contentInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        scroll.automaticallyAdjustsContentInsets = false
        scroll.appearance = NSAppearance(named: .darkAqua)
        context.coordinator.outline = outline
        context.coordinator.showTree()
        return scroll
    }
    func updateNSView(_ view: NSScrollView, context: Context) {
        let c = context.coordinator, old = c.view
        c.view = self
        if old.results != results { if let results { c.show(results) } else { c.showTree() } }
        if old.focus != focus { c.takeFocus() }
    }

    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        var view: FolderTree
        weak var outline: NSOutlineView?
        private var roots: [Node] = []
        /// Kept while searching, so that open folders are still open afterwards.
        private var tree: [Node] = []
        init(_ view: FolderTree) { self.view = view }

        private func place(_ f: Folder) -> Node {
            Node(.folder(f, whole: false)) { [unowned self] in f.opens ? view.folders.inside(f.path).map(place) : [] }
        }
        private func shortcuts(_ title: String, _ paths: [String]) -> [Node] {
            paths.isEmpty ? [] : [Node(.title(title))] + paths.map { Node(.folder(Folder(path: $0, closed: nil, opens: false), whole: true)) }
        }

        func showTree() {
            let first = tree.isEmpty
            if first {
                let recent = view.recent.filter { $0 != view.current && !view.suggested.contains($0) }
                tree = shortcuts("Suggested", view.suggested) + shortcuts("Recent", recent) + [Node(.title("Folders"))] + view.folders.top().map(place)
            }
            roots = tree
            outline?.reloadData()
            if first, let current = view.current { reveal(current) }
        }
        func show(_ found: [Folder]) {
            roots = found.map { Node(.folder($0, whole: true)) }
            outline?.reloadData()
            outline?.scrollRowToVisible(0)
        }
        /// Opens the tree down to the folder that is chosen now.
        private func reveal(_ path: String) {
            guard let outline else { return }
            var level = roots
            while let n = level.first(where: { $0.isPlace && (path == $0.folder!.path || path.hasPrefix($0.folder!.path + "/")) }) {
                if n.folder!.path == path {
                    let row = outline.row(forItem: n)
                    outline.selectRowIndexes([row], byExtendingSelection: false)
                    DispatchQueue.main.async { outline.scrollRowToVisible(row) }
                    return
                }
                outline.expandItem(n)
                level = n.children
            }
        }
        func takeFocus() {
            guard let outline, let row = (0..<outline.numberOfRows).first(where: { (outline.item(atRow: $0) as? Node)?.folder != nil }) else { return }
            outline.window?.makeFirstResponder(outline)
            if view.results != nil || outline.selectedRow < 0 { outline.selectRowIndexes([row], byExtendingSelection: false) }
        }

        @objc func click() { if let outline { choose(outline.clickedRow) } }
        func choose(_ row: Int) {
            guard let outline, row >= 0, let node = outline.item(atRow: row) as? Node, let f = node.folder else { return }
            if f.closed == nil { return view.pick(f.path) }
            guard f.opens else { return }
            if outline.isItemExpanded(node) { outline.collapseItem(node) } else { outline.expandItem(node) }
        }

        func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? Node)?.children.count ?? roots.count }
        func outlineView(_ o: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { (item as? Node)?.children[index] ?? roots[index] }
        func outlineView(_ o: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let n = item as? Node, n.isPlace, n.folder!.opens else { return false }
            // The first level is not read before it is opened: macOS may ask.
            return !n.folder!.path.contains("/") || !n.children.isEmpty
        }
        func outlineView(_ o: NSOutlineView, shouldSelectItem item: Any) -> Bool { (item as? Node)?.folder.map { $0.closed == nil || $0.opens } ?? false }
        func outlineView(_ o: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? { Row() }
        func outlineView(_ o: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? Node else { return nil }
            let cell = Cell(), label = NSTextField(labelWithString: ""), stack = NSStackView()
            stack.spacing = 6
            stack.translatesAutoresizingMaskIntoConstraints = false
            label.lineBreakMode = .byTruncatingMiddle
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            func symbol(_ name: String) {
                let image = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: 11, weight: .regular))!)
                image.contentTintColor = NSColor(Style.muted)
                image.cell?.setAccessibilityElement(false)
                stack.addArrangedSubview(image)
            }
            switch node.kind {
            case .title(let s):
                label.stringValue = s
                label.font = .systemFont(ofSize: 11)
                label.textColor = NSColor(Style.muted)
                stack.addArrangedSubview(label)
            case .folder(let f, let whole):
                symbol(f.closed != nil && !f.opens ? "lock" : "folder")
                label.stringValue = whole ? Home.spoken(f.path) : f.name
                label.font = .systemFont(ofSize: 13)
                label.textColor = NSColor(f.closed == nil ? Style.text : Style.muted)
                stack.addArrangedSubview(label)
                if f.path == view.current { symbol("checkmark") }
                cell.toolTip = f.opens ? Home.spoken(f.path) : f.closed ?? Home.spoken(f.path)
                cell.onPress = { [weak self, weak o] in if let o { self?.choose(o.row(forItem: node)) } }
                cell.setAccessibilityElement(true)
                cell.setAccessibilityRole(.button)
                cell.setAccessibilityLabel((whole ? "Shortcut " : "Folder ") + Home.spoken(f.path))
                cell.setAccessibilityEnabled(f.closed == nil || f.opens)
                cell.setAccessibilityValue(f.path == view.current ? "current" : f.closed ?? "")
            }
            cell.addSubview(stack)
            NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                                         stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -14),
                                         stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
            return cell
        }
    }
}
