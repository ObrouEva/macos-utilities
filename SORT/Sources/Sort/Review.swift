import AppKit
import Quartz
import SortCore
import SwiftUI

// What is reviewed apart from the plain proposals: duplicates, doubtful files,
// similar files, and several files at once.

enum Section: String, CaseIterable {
    case duplicates, check, similar, bin, unidentified, protected
    var title: String {
        switch self {
        case .duplicates: return "Duplicates"
        case .check: return "To check"
        case .similar: return "Similar, not identical"
        case .bin: return "Move to Bin"
        case .unidentified: return "Unidentified files"
        case .protected: return "Protected"
        }
    }
    var symbol: String {
        switch self {
        case .duplicates: return "doc.on.doc"
        case .check: return "exclamationmark.circle"
        case .similar: return "square.on.square.dashed"
        case .bin: return "trash"
        case .unidentified: return "questionmark.circle"
        case .protected: return "lock"
        }
    }
}

@MainActor extension Model {
    /// The section a file is reviewed in. Nil for one that is simply proposed.
    func section(_ p: Proposal) -> Section? {
        if p.status == .protected { return .protected }
        if p.binned { return .bin }
        if identicalPaths.contains(p.id) { return .duplicates }
        if findings.doubts[p.id] != nil { return .check }
        if similarPaths.contains(p.id) { return .similar }
        return p.destination == nil ? .unidentified : nil
    }
    func files(_ s: Section) -> [Proposal] { proposals.filter { section($0) == s } }

    /// Holds back what needs a look first, and tells each copy about the others.
    func apply(_ found: Findings) {
        findings = found
        identicalPaths = Set(found.identical.flatMap { $0.copies.map(\.path) })
        similarPaths = Set(found.similar.flatMap { $0.copies.map(\.path) })
        keepers = [:]
        var twins: [String: [SortCore.Copy]] = [:], spare: Set<String> = Set(found.doubts.keys)
        for g in found.identical {
            for c in g.copies { twins[c.path] = g.copies.filter { $0 != c } }
            spare.formUnion(g.copies.dropFirst().map(\.path))
        }
        for i in proposals.indices {
            proposals[i].twins = twins[proposals[i].id] ?? []
            if spare.contains(proposals[i].id) { proposals[i].hold() }
        }
    }

    // MARK: Duplicates

    func keeper(_ g: CopyGroup) -> String { keepers[g.id] ?? g.copies[0].path }
    func keep(_ path: String) {
        guard let g = findings.identical.first(where: { $0.copies.contains { $0.path == path } }) else { return }
        keepers[g.id] = path
        bin([path], false)
    }
    /// Stages every other copy that was scanned. Organised copies are never touched.
    func binOthers(_ g: CopyGroup) {
        let kept = keeper(g)
        bin([kept], false)
        bin(g.copies.filter { $0.isScanned && $0.path != kept }.map(\.path), true)
    }
    func canBinOthers(_ g: CopyGroup) -> Bool { g.copies.contains { $0.isScanned && $0.path != keeper(g) && proposal($0.path)?.binned == false } }
    func losesAll(_ g: CopyGroup) -> Bool { g.copies.allSatisfy { proposal($0.path)?.isBinning == true } }
    var recoverable: Int64 { findings.identical.reduce(0) { $0 + $1.recoverable } }

    // MARK: Selecting

    /// What is on the screen, in order.
    var visible: [String] {
        var order = groups.flatMap(\.ids), seen: Set<String> = []
        for s in Section.allCases where !collapsed.contains(s) {
            switch s {
            case .duplicates: order += findings.identical.flatMap { g in g.copies.map(\.path) }
            case .similar: order += findings.similar.flatMap { g in g.copies.map(\.path) }
            default: order += files(s).map(\.id)
            }
        }
        return order.filter { seen.insert($0).inserted }
    }
    func click(_ path: String, _ flags: NSEvent.ModifierFlags) {
        if flags.contains(.shift), let anchor, let range = range(anchor, path) {
            selection = flags.contains(.command) ? selection.union(range) : Set(range)
        } else if flags.contains(.command) {
            if selection.remove(path) == nil { selection.insert(path) }
            anchor = path
        } else {
            selection = [path]
            anchor = path
        }
        focus = path
    }
    private func range(_ a: String, _ b: String) -> [String]? {
        let v = visible
        guard let i = v.firstIndex(of: a), let j = v.firstIndex(of: b) else { return nil }
        return Array(v[min(i, j)...max(i, j)])
    }
    func step(_ by: Int, extending: Bool) {
        let v = visible
        guard !v.isEmpty else { return }
        let now = focus.flatMap { v.firstIndex(of: $0) }
        let next = v[now.map { min(max($0 + by, 0), v.count - 1) } ?? (by > 0 ? 0 : v.count - 1)]
        click(next, extending ? .shift : [])
        stepped = next
    }
    func selectAll() {
        selection = Set(visible)
        anchor = visible.first
    }
    func clearSelection() {
        selection = []
        anchor = nil
        focus = nil
        stepped = nil
    }
    /// Those of the selected files something can be decided for.
    var selected: [String] { proposals.filter { selection.contains($0.id) && $0.status != .protected }.map(\.id) }
    /// In the order of the screen, for Quick Look.
    var previewed: [URL] { visible.filter(selection.contains).map { home.url($0) } }
    func quickLook(_ paths: [String]) {
        selection = Set(paths)
        anchor = paths.first
        focus = paths.first
        onQuickLook()
    }
}

// MARK: - Views

/// A heading that opens and closes what is under it.
struct SectionHeader: View {
    @ObservedObject var model: Model
    let section: Section, count: Int
    let detail: String?
    var body: some View {
        let open = !model.collapsed.contains(section)
        Button {
            if open { model.collapsed.insert(section) } else { model.collapsed.remove(section) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: section.symbol).font(.system(size: 13)).foregroundColor(Style.muted).frame(width: 18).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(section.title).plain()
                    if let detail { Text(detail).quiet().fixedSize(horizontal: false, vertical: true) }
                }
                Spacer()
                Text("\(count)").quiet(12)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundColor(Style.muted)
                    .rotationEffect(.degrees(open ? 90 : 0)).padding(.top, 3).padding(.trailing, 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.top, 14).padding(.bottom, 6)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel("Section \(section.title)").accessibilityValue(open ? "open" : "closed").accessibilityHint(detail ?? "")
        .accessibilityAction { if open { model.collapsed.insert(section) } else { model.collapsed.remove(section) } }
    }
}

/// One line of the preview.
struct Line: Identifiable {
    enum Kind {
        /// Several files for one folder.
        case group(Model.Group)
        case section(Section, count: Int, detail: String?)
        case copies(CopyGroup, first: Bool)
        /// `detail` replaces the reason; `indented` under a heading that already says where it goes.
        case file(Proposal, detail: String?, indented: Bool)
        /// Shown for comparison only.
        case copy(SortCore.Copy, detail: String)
        case note(String), hairline(CGFloat)
    }
    /// Unique, and different once a file is in another section: a lazy list would otherwise show it as it was.
    let id: String
    let kind: Kind
    var path: String? {
        switch kind {
        case .file(let p, _, _): return p.id
        case .copy(let c, _): return c.path
        default: return nil
        }
    }
}

@MainActor extension Model {
    /// The whole preview, from top to bottom.
    var lines: [Line] {
        var lines: [Line] = [], members: [Section: [Proposal]] = [:]
        let byPath = Dictionary(proposals.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for p in proposals { if let s = section(p) { members[s, default: []].append(p) } }
        func add(_ id: String, _ kind: Line.Kind) { lines.append(Line(id: id, kind: kind)) }

        for g in groups {
            let files = g.ids.compactMap { byPath[$0] }
            if files.count > 1 { add("group \(g.id)", .group(g)) }
            for p in files { add("group \(g.id) \(p.id)", .file(p, detail: nil, indented: files.count > 1)) }
            add("end \(g.id)", .hairline(files.count > 1 ? 12 : 7))
        }
        func heading(_ s: Section, _ count: Int, _ detail: String?) -> Bool {
            guard count > 0 else { return false }
            add("section \(s)", .section(s, count: count, detail: detail))
            return !collapsed.contains(s)
        }
        func files(_ s: Section, _ detail: String?) {
            let files = members[s] ?? []
            if heading(s, files.count, detail) { for p in files { add("\(s) \(p.id)", .file(p, detail: nil, indented: false)) } }
            if !files.isEmpty { add("end \(s)", .hairline(8)) }
        }
        func copies(_ s: Section, _ groups: [CopyGroup], _ detail: String) {
            if heading(s, groups.count, detail) {
                for g in groups {
                    let same = g.kind == .identical, kept = keeper(g)
                    add("\(s) \(g.id)", .copies(g, first: g.id == groups.first?.id))
                    for c in g.copies {
                        let about = "\(Home.spoken(c.folder)) · \(Line.size(c.size)) · \(Line.date.string(from: c.added))"
                            + (same && c.path == kept ? " · Keep: \(keepers[g.id] == nil ? g.why : "chosen by you")" : "")
                        if let p = byPath[c.path], !p.binned {
                            add("\(s) \(g.id) \(c.path)", .file(p, detail: about, indented: false))
                        } else {
                            add("\(s) \(g.id) copy \(c.path)", .copy(c, detail: about + (c.isScanned ? " · Going to the Bin" : "")))
                        }
                    }
                    if same, losesAll(g) { add("\(s) \(g.id) note", .note("Every copy would go to the Bin.")) }
                }
            }
            if !groups.isEmpty { add("end \(s)", .hairline(14)) }
        }
        copies(.duplicates, findings.identical, "Up to \(Line.size(recoverable)) recoverable, once you empty the Bin.")
        files(.check, "Empty, damaged or blank. Look before deciding.")
        copies(.similar, findings.similar, "Alike, but not the same file. Compare them yourself.")
        files(.bin, "Can be undone until you empty the Bin.")
        files(.unidentified, "Remain untouched unless you choose otherwise.")
        files(.protected, nil)
        if proposals.isEmpty { add("nothing", .note("Nothing to organise here.")) }
        return lines
    }
}

extension Line {
    static func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    static let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMM yyyy"
        return f
    }()
}

struct LineView: View {
    @ObservedObject var model: Model
    let line: Line
    var body: some View {
        switch line.kind {
        case .group(let g): group(g).padding(.top, 12).padding(.bottom, 6)
        case .section(let s, let count, let detail): SectionHeader(model: model, section: s, count: count, detail: detail)
        case .copies(let g, let first): copies(g).padding(.top, first ? 6 : 12).padding(.bottom, 4)
        case .file(let p, let detail, let indented):
            FileRow(model: model, file: p, detail: detail, placed: indented).padding(.leading, indented ? 28 : 0)
                .padding(.vertical, 5).padding(.top, model.section(p) == nil && !indented ? 7 : 0)
        case .copy(let c, let detail): copy(c, detail).padding(.vertical, 5)
        case .note(let text): Text(text).plain(12).padding(.leading, 28).padding(.vertical, 6)
        case .hairline(let space): Hairline().padding(.top, space)
        }
    }

    private func group(_ g: Model.Group) -> some View {
        let ids = Set(g.ids), files = model.proposals.filter { ids.contains($0.id) }, on = files.filter(\.included).count
        return HStack(spacing: 10) {
            Button { model.include(g.ids, on != files.count) } label: { Tick(on: on == files.count, some: on > 0 && on < files.count) }
                .buttonStyle(.plain).accessibilityLabel("All files for \(Home.spoken(g.destination))")
                .accessibilityValue(on == files.count ? "on" : on == 0 ? "off" : "mixed")
            Text("↳").quiet(12)
            Text(Home.spoken(g.destination)).plain().lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(count(files.count, "file")).quiet(12)
            FolderMenu(model: model, ids: g.ids, current: g.destination, name: Home.spoken(g.destination))
        }
    }

    private func copies(_ g: CopyGroup) -> some View {
        HStack(spacing: 10) {
            Text(title(g)).plain(13)
            Spacer()
            Button("Compare") { model.quickLook(g.copies.map(\.path)) }.buttonStyle(Quiet()).accessibilityLabel("Compare \(g.copies[0].name)")
            if g.kind == .identical {
                Button("Others to Bin") { model.binOthers(g) }.buttonStyle(Quiet()).disabled(!model.canBinOthers(g) || model.busy != nil)
                    .accessibilityLabel("Others to Bin, keeping \((model.keeper(g) as NSString).lastPathComponent)")
            }
        }
        .padding(.leading, 28).padding(.trailing, 8)
    }
    private func title(_ g: CopyGroup) -> String {
        switch g.kind {
        case .identical: return "\(g.copies.count) identical files, \(Line.size(g.copies[0].size)) each"
        case .similar(let why): return why
        }
    }

    private func copy(_ c: SortCore.Copy, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Color.clear.frame(width: 18, height: 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(c.name).plain().fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(detail).quiet(12).lineLimit(2)
            }
            .accessibilityElement(children: .combine).opacity(c.isScanned ? 0.5 : 1)
            Spacer(minLength: 0)
        }
        .selectable(model, c.path)
    }
}

/// What can be done with several files at once. It only changes the plan.
struct SelectionBar: View {
    @ObservedObject var model: Model
    var body: some View {
        let ids = model.selected
        HStack(spacing: 14) {
            Text("\(ids.count) selected").plain(13)
            Spacer()
            FolderButton(model: model, current: nil) { model.choose($0, for: ids) } label: { Text("Move to…") }
                .buttonStyle(Quiet()).accessibilityLabel("Destination for the selection")
            Button("Move to Bin") { model.bin(ids, true) }.buttonStyle(Quiet()).accessibilityLabel("Move the selection to the Bin")
            Button("Leave Untouched") { model.choose(nil, for: ids) }.buttonStyle(Quiet()).accessibilityLabel("Leave the selection untouched")
            Button { model.clearSelection() } label: { Image(systemName: "xmark").font(.system(size: 11)) }.buttonStyle(Quiet()).accessibilityLabel("Clear the selection")
        }
        .padding(.horizontal, 12).frame(height: 34).background(RoundedRectangle(cornerRadius: 8).fill(Style.raised))
        .disabled(model.busy != nil).padding(.top, 10)
    }
}

extension View {
    /// Click, Command-click and Shift-click, as in Finder.
    func selectable(_ model: Model, _ path: String) -> some View {
        let on = model.selection.contains(path)
        return contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? Style.raised : .clear).padding(.horizontal, -6))
            .onTapGesture { model.click(path, NSApp.currentEvent?.modifierFlags ?? []) }
            .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Quick Look

/// Feeds the panel of macOS with the selected files. It reads them, and changes nothing.
@MainActor final class QuickLook: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private let model: Model
    private var urls: [URL] = []
    init(model: Model) { self.model = model }

    static var isOpen: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }
    func toggle() {
        if Self.isOpen { return close() }
        guard !model.previewed.isEmpty else { return }
        QLPreviewPanel.shared().makeKeyAndOrderFront(nil)
    }
    func close() { if Self.isOpen { QLPreviewPanel.shared().orderOut(nil) } }
    func begin(_ panel: QLPreviewPanel) {
        urls = model.previewed
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
    }
    func end(_ panel: QLPreviewPanel) {
        panel.dataSource = nil
        panel.delegate = nil
    }
    /// Follows the selection while it is open.
    func refresh() {
        guard Self.isOpen else { return }
        if model.screen != .preview || model.previewed.isEmpty { return close() }
        guard urls != model.previewed, let panel = QLPreviewPanel.shared(), panel.dataSource === self else { return }
        urls = model.previewed
        panel.reloadData()
        panel.currentPreviewItemIndex = 0
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { MainActor.assumeIsolated { urls.count } }
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { urls.indices.contains(index) ? urls[index] as NSURL : nil }
    }
    /// Up and down go through the list behind; left and right through several selected files.
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, [125, 126].contains(event.keyCode) else { return false }
        let by = event.keyCode == 125 ? 1 : -1
        MainActor.assumeIsolated { model.step(by, extending: false) }
        return true
    }
}
