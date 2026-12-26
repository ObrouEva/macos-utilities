import SortCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: Model
    /// The rule being edited; its id is new for a new rule.
    @State private var editing: Rule?
    private static let date: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMMM yyyy, HH:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    title("History")
                    if model.history.isEmpty { Text("Nothing organised yet.").quiet().padding(.bottom, 6) }
                    ForEach(model.history) { batch in
                        let left = batch.organised.count
                        row(Self.date.string(from: batch.date), detail(batch)) {
                            if left > 0 {
                                Button("Undo") { model.undo(batch.id) }.buttonStyle(Pill(filled: false, wide: false, height: 28))
                                    .disabled(model.busy != nil).accessibilityLabel("Undo \(Self.date.string(from: batch.date))")
                            }
                        }
                    }
                    Hairline().padding(.vertical, 14)

                    HStack {
                        title("Rules")
                        Spacer()
                        Button("New rule") { editing = Rule(destination: "") }.buttonStyle(Quiet()).padding(.bottom, 8)
                    }
                    if let e = editing, !model.book.rules.contains(where: { $0.id == e.id }) { editor(e, isNew: true) }
                    ForEach(model.book.rules) { rule in
                        if editing?.id == rule.id { editor(rule, isNew: false) } else {
                            HStack(alignment: .top, spacing: 10) {
                                Button { model.switchRule(rule.id, !rule.on) } label: { Tick(on: rule.on) }.buttonStyle(.plain)
                                    .accessibilityLabel("Rule: \(rule.summary)").accessibilityValue(rule.on ? "on" : "off")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(rule.summary).plain(13).lineLimit(2)
                                    Text("↳ \(Home.spoken(rule.destination))" + (rule.isPaused ? " · Paused after corrections" : "")
                                        + (rule.name.isEmpty ? "" : " · Named “\(rule.name)”")).quiet(12).lineLimit(1)
                                }
                                .accessibilityElement(children: .combine)
                                Spacer(minLength: 8)
                                Button("Edit") { editing = rule }.buttonStyle(Quiet()).accessibilityLabel("Edit rule: \(rule.summary)")
                            }
                            .padding(.vertical, 6)
                        }
                    }
                    Hairline().padding(.vertical, 14)

                    row("Screenshots folder", Home.spoken(model.book.screenshots)) {
                        Button("Change…") { model.pickScreenshots() }.buttonStyle(Pill(filled: false, wide: false, height: 28))
                    }
                    row("Read documents", "Only when a name says too little. Nothing is kept.") {
                        Button(model.book.readDocuments ? "On" : "Off") { model.toggleDocuments() }
                            .buttonStyle(Pill(filled: false, wide: false, height: 28)).accessibilityLabel("Read documents")
                            .accessibilityValue(model.book.readDocuments ? "on" : "off")
                    }
                    row("Read text in images", "Screenshots, photos and scanned documents.") {
                        Button(model.book.readImages ? "On" : "Off") { model.toggleImages() }
                            .buttonStyle(Pill(filled: false, wide: false, height: 28)).accessibilityLabel("Read text in images")
                            .accessibilityValue(model.book.readImages ? "on" : "off")
                    }
                    row("Compare files", "Finds duplicates, and empty, damaged or blank files.") {
                        Button(model.book.compare ? "On" : "Off") { model.toggleCompare() }
                            .buttonStyle(Pill(filled: false, wide: false, height: 28)).accessibilityLabel("Compare files")
                            .accessibilityValue(model.book.compare ? "on" : "off")
                    }
                    row("Open SORT from any app", nil) {
                        Button(model.recording ? "Type a shortcut" : model.shortcutLabel) { model.toggleRecording() }
                            .buttonStyle(Pill(filled: false, wide: false, height: 28)).accessibilityLabel("Shortcut")
                    }
                    row("Open at login", nil) {
                        Button(model.opensAtLogin ? "On" : "Off") { model.toggleLogin() }
                            .buttonStyle(Pill(filled: false, wide: false, height: 28)).accessibilityLabel("Open at login")
                    }
                    row("Rules file", nil) {
                        Button("Show in Finder") { model.showData() }.buttonStyle(Pill(filled: false, wide: false, height: 28))
                    }
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development")")
                        .quiet(12).padding(.top, 10)
                }
                .padding(.trailing, 2)
            }
            Message(text: model.message)
            Button("Back") { model.closeSettings() }.buttonStyle(Pill(filled: false)).padding(.top, 12)
                .disabled(model.busy != nil)
        }
        .frame(maxHeight: .infinity)
    }

    private func detail(_ b: Batch) -> String {
        var parts: [String] = []
        let kept = b.organised.count - b.binned.count
        if kept > 0 { parts.append("\(count(kept, "file")) organised") }
        if !b.binned.isEmpty { parts.append("\(b.binned.count) in the Bin") }
        let renamed = b.organised.filter(\.isRenaming).count
        if renamed > 0 { parts.append("\(renamed) renamed") }
        if !b.returned.isEmpty { parts.append("\(count(b.returned.count, "file")) returned") }
        if !b.skipped.isEmpty { parts.append("\(count(b.skipped.count, "file")) skipped") }
        return parts.joined(separator: " · ")
    }
    private func title(_ s: String) -> some View { Text(s).quiet().padding(.bottom, 8) }
    private func row<B: View>(_ name: String, _ detail: String?, @ViewBuilder _ button: () -> B) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).plain()
                if let detail { Text(detail).quiet(12).lineLimit(1) }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            button()
        }
        .frame(minHeight: 40)
    }

    // MARK: Editing a rule

    private func editor(_ rule: Rule, isNew: Bool) -> some View {
        RuleEditor(model: model, rule: rule, isNew: isNew) { editing = nil }.id(rule.id).padding(.vertical, 6)
    }
}

struct RuleEditor: View {
    @ObservedObject var model: Model
    @State private var rule: Rule
    @State private var words: String
    @State private var origins: String
    @State private var types: String
    @State private var creators: String
    @State private var sure = false
    private let isNew: Bool, close: () -> Void

    init(model: Model, rule: Rule, isNew: Bool, close: @escaping () -> Void) {
        self.model = model; self.isNew = isNew; self.close = close
        _rule = State(initialValue: rule)
        _words = State(initialValue: rule.words.joined(separator: ", "))
        _origins = State(initialValue: rule.origins.joined(separator: ", "))
        _types = State(initialValue: rule.types.joined(separator: ", "))
        _creators = State(initialValue: rule.creators.joined(separator: ", "))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            field("Name contains", $words, "algebra, algèbre")
            field("From", $origins, "example.org/course")
            field("Type", $types, "pdf, image")
            field("Made with", $creators, "")
            field("Destination", $rule.destination, "Documents/…")
            field("New name", $rule.name, "{title}")
            Button { rule.inside.toggle() } label: {
                HStack(spacing: 8) {
                    Tick(on: rule.inside)
                    Text("Also look for these words inside files").plain(13)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Look inside files").accessibilityValue(rule.inside ? "on" : "off")
            Text("Separate alternatives with commas. Every condition you fill in must match. The new name is only suggested for generic names, and can use {title}, {date} and {month}.").quiet(12)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Save") { save() }.buttonStyle(Pill(wide: false, height: 28)).accessibilityLabel("Save rule")
                FolderButton(model: model, current: rule.destination.isEmpty ? nil : rule.destination) { rule.destination = $0 } label: { Text("Choose Folder…") }
                    .buttonStyle(Pill(filled: false, wide: false, height: 28))
                Button("Cancel") { model.message = nil; close() }.buttonStyle(Pill(filled: false, wide: false, height: 28))
                Spacer()
                if !isNew {
                    Button(sure ? "Remove this rule?" : "Remove") {
                        if sure { model.removeRule(rule.id); close() } else { sure = true }
                    }
                    .buttonStyle(Quiet())
                }
            }
        }
        .padding(14).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Style.line))
    }

    private func field(_ name: String, _ value: Binding<String>, _ hint: String) -> some View {
        HStack {
            Text(name).quiet(12).frame(width: 96, alignment: .leading)
            TextField(hint, text: value).textFieldStyle(.plain).font(.system(size: 13)).foregroundColor(Style.text)
                .padding(.horizontal, 8).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(Style.raised)).accessibilityLabel(name)
        }
    }
    private func save() {
        func list(_ s: String) -> [String] { s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        rule.words = list(words)
        rule.origins = list(origins)
        rule.types = list(types)
        rule.creators = list(creators)
        rule.destination = rule.destination.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        rule.name = rule.name.trimmingCharacters(in: .whitespaces)
        rule.corrections = 0
        if model.setRule(rule) { close() }
    }
}
