import SortCore
import SwiftUI

struct RootView: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("SORT").font(.system(size: 14, weight: .medium)).kerning(4).foregroundColor(Style.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if model.screen != .settings {
                    Button { model.openSettings() } label: { Image(systemName: "gearshape").font(.system(size: 14)) }
                        .buttonStyle(Quiet()).accessibilityLabel("Settings").disabled(model.busy != nil)
                }
            }
            .padding(.bottom, 14)
            switch model.screen {
            case .select: SelectView(model: model)
            case .preview: PreviewView(model: model)
            case .done: if let batch = model.batch { DoneView(model: model, batch: batch) }
            case .settings: SettingsView(model: model)
            }
        }
        .padding(.horizontal, Style.margin).padding(.top, 20).padding(.bottom, Style.margin)
        .frame(width: MainWindow.width, alignment: .topLeading)
        .background(Style.background)
        .environment(\.colorScheme, .dark)
    }
}

struct Message: View {
    let text: String?
    var body: some View {
        if let text {
            Text(text).plain(13).fixedSize(horizontal: false, vertical: true).padding(.vertical, 8).accessibilityIdentifier("message")
        }
    }
}

// MARK: - 1. Select

struct SelectView: View {
    @ObservedObject var model: Model
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Source folders").quiet().padding(.bottom, 8)
            ForEach(Source.allCases, id: \.self) { source in
                let there = model.exists(source), on = model.sources.contains(source) && there
                Button {
                    if on { model.sources.remove(source) } else { model.sources.insert(source) }
                } label: {
                    HStack(spacing: 10) {
                        Tick(on: on)
                        Text(source.title).plain()
                        if there && source == .documents { Text("Loose files only").quiet(12) }
                        if !there { Text("\(Home.spoken(source.folder(screenshots: model.book.screenshots))) does not exist yet").quiet(12) }
                        Spacer()
                    }
                    .frame(height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!there || model.busy != nil).opacity(there ? 1 : 0.6)
                .accessibilityLabel(source.title).accessibilityValue(on ? "on" : "off")
                .accessibilityHint(source == .documents ? "Loose files only" : "")
            }
            Hairline().padding(.vertical, 14)
            Text("Files to organise").quiet().padding(.bottom, 8)
            ForEach(Scope.allCases, id: \.self) { scope in
                Button { model.scope = scope } label: {
                    HStack(spacing: 10) {
                        Tick(on: model.scope == scope, round: true)
                        Text(scope.title).plain()
                        Spacer()
                    }
                    .frame(height: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(model.busy != nil)
                .accessibilityLabel(scope.title).accessibilityValue(model.scope == scope ? "on" : "off")
            }
            Message(text: model.message)
            Button(model.busy ?? "Organise files") { if model.canCancel { model.cancelScan() } else { model.scan() } }
                .buttonStyle(Pill()).disabled(!model.canScan && !model.canCancel).padding(.top, 12)
        }
    }
}

// MARK: - 2. Preview

struct PreviewView: View {
    @ObservedObject var model: Model
    var body: some View {
        let lines = model.lines
        VStack(alignment: .leading, spacing: 0) {
            Text("Proposed organisation").font(.system(size: 22, weight: .semibold)).foregroundColor(Style.text)
            Text(summary).quiet().padding(.top, 6).padding(.bottom, 14).accessibilityIdentifier("total")
            Hairline()
            ScrollViewReader { scroll in
                ScrollView(showsIndicators: false) {
                    // One row for each line, never a view that holds several: SwiftUI only guesses the
                    // height of what is not on the screen, and with tall groups in between, scrolling
                    // to a row could keep it guessing for ever.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(lines) { LineView(model: model, line: $0) }
                    }
                    .padding(.horizontal, 6)
                }
                .padding(.horizontal, -6)
                .onChange(of: model.stepped) { path in if let line = lines.first(where: { $0.path == path }), path != nil { scroll.scrollTo(line.id) } }
            }
            if model.selected.count > 1 { SelectionBar(model: model) }
            Message(text: model.message)
            HStack(spacing: 8) {
                Button("Back") { model.back() }.buttonStyle(Pill(filled: false, wide: false)).disabled(model.busy != nil)
                Button(model.busy ?? "Approve \(model.approval)") { model.approve() }
                    .buttonStyle(Pill()).disabled(!model.canApprove).accessibilityIdentifier("approve")
            }
            .padding(.top, 12)
        }
        .frame(maxHeight: .infinity)
    }

    private var summary: String {
        let shown = model.proposals.filter { !$0.binned && $0.status != .protected }
        let moves = shown.filter { $0.destination != nil && ($0.included || !$0.held) }.count
        let names = shown.filter { $0.naming != nil }.count, toBin = model.proposals.contains(where: \.binned)
        return [count(moves, "proposed movement"), names > 0 ? count(names, "suggested name") : nil, toBin ? "\(model.binning) to Bin" : nil,
                "No files \(names > 0 || toBin ? "changed" : "moved") yet"].compactMap { $0 }.joined(separator: " · ")
    }
}

struct FileRow: View {
    @ObservedObject var model: Model
    let file: Proposal
    /// Instead of the reason: what tells it from its copies.
    var detail: String?
    /// Under a heading that already says where it goes.
    var placed = false
    private var destination: String? { file.binned || placed ? nil : file.destination }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            line
            if let destination {
                HStack(spacing: 6) {
                    Text("↳").quiet(12)
                    Text(Home.spoken(destination)).plain(13).lineLimit(1).truncationMode(.middle)
                }
                .padding(.leading, 28).padding(.top, -2).opacity(file.isMoving ? 1 : 0.5)
            }
            if file.stem != nil && !file.binned { NewName(model: model, file: file).padding(.leading, 28) }
            if let why = model.problems[file.id] { Text(why).plain(12).padding(.leading, 28) }
        }
        .selectable(model, file.id)
    }
    private var about: String {
        if let detail { return detail }
        let folder = Home.spoken((file.item.path as NSString).deletingLastPathComponent)
        let doubt = model.findings.doubts[file.id].map { [$0] } ?? []
        let why = file.binned ? ["Chosen by you"] : [file.reason] + (file.canRename && file.stem == nil ? ["Name kept"] : [])
        return ([folder] + doubt + why).joined(separator: " · ")
    }
    private var line: some View {
        HStack(alignment: .top, spacing: 10) {
            if file.destination != nil || file.binned {
                Button { model.include([file.id], !file.included) } label: { Tick(on: file.included) }
                    .buttonStyle(.plain).accessibilityLabel(file.item.name).accessibilityValue(file.included ? "on" : "off")
            } else {
                Color.clear.frame(width: 18, height: 1)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(file.item.name).plain().fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(about).quiet(12).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
            .opacity((file.destination != nil || file.binned) && !file.isGoing ? 0.5 : 1)
            Spacer(minLength: 8)
            if file.status != .protected {
                FolderMenu(model: model, ids: [file.id], current: file.destination, name: file.item.name, file: file)
            }
        }
    }
}

/// The new name, approved or rejected apart from the movement. The extension cannot be edited.
struct NewName: View {
    @ObservedObject var model: Model
    let file: Proposal
    var body: some View {
        HStack(spacing: 8) {
            Button { model.keepName(file.id, file.renamed) } label: { Tick(on: file.renamed) }
                .buttonStyle(.plain).accessibilityLabel("Rename \(file.item.name)").accessibilityValue(file.renamed ? "on" : "off")
            HStack(spacing: 0) {
                TextField("New name", text: Binding(get: { file.stem ?? "" }, set: { if $0 != file.stem { model.rename(file.id, to: $0) } }))
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundColor(Style.text)
                    .accessibilityLabel("New name for \(file.item.name)")
                Text(file.ending).quiet(13)
            }
            .padding(.horizontal, 8).frame(height: 26).background(RoundedRectangle(cornerRadius: 5).fill(Style.raised))
            .opacity(file.renamed ? 1 : 0.5)
        }
        .disabled(model.busy != nil)
        .help(file.naming?.why ?? "Chosen by you")
        if let why = file.naming?.why { Text(why).quiet(12).padding(.leading, 26) }
    }
}

/// Where files go, and what else can be done with one.
struct FolderMenu: View {
    @ObservedObject var model: Model
    let ids: [String], current: String?, name: String
    var file: Proposal?
    var body: some View {
        HStack(spacing: 10) {
            if file?.binned != true {
                FolderButton(model: model, current: current, suggested: model.suggestions(file)) { model.choose($0, for: ids) } label: {
                    Text(current == nil ? "Choose" : "Change").font(.system(size: 12))
                }
                .buttonStyle(Quiet()).accessibilityLabel("Destination for \(name)")
            }
            Menu {
                if current != nil, file?.binned != true { Button("Leave Untouched") { model.choose(nil, for: ids) } }
                if let file {
                    if file.canRename, file.stem == nil, !file.binned {
                        Button("Rename…") { model.rename(file.id, to: Naming.split(file.item.name).stem) }
                    }
                    if model.identicalPaths.contains(file.id), !file.binned { Button("Keep This Copy") { model.keep(file.id) } }
                    Button("Quick Look") { model.quickLook([file.id]) }
                    Button("Show in Finder") { model.reveal(file.id) }
                    Divider()
                    Button(file.binned ? "Do Not Move to Bin" : "Move to Bin") { model.bin([file.id], !file.binned) }
                }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Style.muted)
            .accessibilityLabel("Actions for \(name)")
        }
        .disabled(model.busy != nil)
    }
}

// MARK: - 3. Done

struct DoneView: View {
    @ObservedObject var model: Model
    let batch: Batch
    var body: some View {
        let moved = batch.organised, back = batch.returned
        let problems = model.undone ? moved : batch.skipped
        VStack(spacing: 0) {
            Image(systemName: model.undone ? "arrow.uturn.backward.circle" : moved.isEmpty ? "exclamationmark.circle" : "checkmark.circle")
                .font(.system(size: 26)).foregroundColor(Style.text).padding(.top, 8).padding(.bottom, 10).accessibilityHidden(true)
            Text(model.undone ? "Organisation undone" : moved.isEmpty ? "Nothing was moved" : "Organisation complete")
                .font(.system(size: 22, weight: .semibold)).foregroundColor(Style.text)
            VStack(spacing: 5) {
                if model.undone {
                    Text("\(count(back.count, "file")) returned").quiet().accessibilityIdentifier("returned")
                    if !moved.isEmpty { Text("\(count(moved.count, "file")) could not be returned").quiet() }
                } else {
                    let renamed = moved.filter(\.isRenaming).count
                    let binned = batch.binned.count
                    if moved.count > binned || binned == 0 { Text("\(count(moved.count - binned, "file")) organised\(renamed > 0 ? " · \(renamed) renamed" : "")").quiet().accessibilityIdentifier("organised") }
                    if binned > 0 { Text("\(count(binned, "file")) moved to the Bin").quiet().accessibilityIdentifier("binned") }
                    if !batch.skipped.isEmpty { Text("\(count(batch.skipped.count, "file")) skipped").quiet().accessibilityIdentifier("skipped") }
                    if model.remaining > 0 { Text("\(count(model.remaining, "file")) still unclassified").quiet().accessibilityIdentifier("remaining") }
                }
            }
            .padding(.top, 8).padding(.bottom, 18)
            if !problems.isEmpty { ProblemList(moves: problems).padding(.bottom, 16) }
            if let s = model.suggestion {
                VStack(alignment: .leading, spacing: 6) {
                    let known = model.book.rules.contains { $0.id == s.rule.id }
                    Text(known ? "Name files like this from now on?" : "New rule?").quiet(12)
                    Text(s.rule.summary).plain(13).fixedSize(horizontal: false, vertical: true)
                    Text("↳ \(Home.spoken(s.rule.destination))").plain(13)
                    if known { Text("New name: \(s.rule.name)").plain(13) }
                    Text("You chose this for \(count(s.files, "file")). It will only change what SORT proposes.").quiet(12)
                    HStack(spacing: 8) {
                        Button("Add") { model.addSuggestion() }.buttonStyle(Pill(wide: false, height: 28)).accessibilityLabel("Add rule")
                        Button("Not now") { model.declineSuggestion() }.buttonStyle(Pill(filled: false, wide: false, height: 28))
                    }
                    .padding(.top, 4)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Style.line)).padding(.bottom, 16)
            }
            Message(text: model.message)
            if !moved.isEmpty {
                Button(model.busy ?? (model.undone ? "Try again" : "Undo organisation")) { model.undo(batch.id) }
                    .buttonStyle(Pill(filled: false)).disabled(model.busy != nil).padding(.bottom, 10)
            }
            Button("Done") { model.finish() }.buttonStyle(Pill()).disabled(model.busy != nil)
        }
        .frame(maxWidth: .infinity)
    }
}

struct ProblemList: View {
    let moves: [Move]
    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(moves) { m in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.name).plain(13).lineLimit(1).truncationMode(.middle)
                        if let why = m.problem { Text(why).quiet(12) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: min(CGFloat(moves.count) * 42, 168))
    }
}

func count(_ n: Int, _ what: String) -> String { "\(n) \(what)\(n == 1 ? "" : "s")" }
