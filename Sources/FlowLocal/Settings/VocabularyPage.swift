import SwiftUI

struct VocabularyPage: View {
    @ObservedObject var app: AppController
    let kind: SpokenRule.Kind
    @State private var editing: SpokenRule?
    @State private var removing: SpokenRule?
    @State private var query = ""

    private var words: Bool { kind == .word }
    private var all: [SpokenRule] { app.settings.rules.filter { $0.kind == kind } }
    private var filtered: [SpokenRule] {
        all.filter { rule in
            query.isEmpty || rule.spoken.localizedCaseInsensitiveContains(query) ||
                rule.written.localizedCaseInsensitiveContains(query)
        }.sorted { $0.spoken.localizedStandardCompare($1.spoken) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(words ? "Teach Flow Local the spelling of a name or a term it often mishears."
                       : "Turn a short spoken cue into a saved reply, address or prompt.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if app.settings.cleanup == .verbatim {
                Label("Select Light or Smart cleanup to apply your entries.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
            }
            if words {
                VStack(spacing: 0) {
                    SettingRow("Learn from corrections", detail: "Fix a spelling twice to save it. For 15 seconds, Flow checks only the text it just inserted in supported fields.") {
                        Toggle("Learn from corrections", isOn: $app.settings.learnsCorrections).flowSwitch()
                    }
                    Divider()
                    SettingRow("Developer vocabulary", detail: "Use spellings like GitHub, SwiftUI, Codex and Wispr Flow.") {
                        Toggle("Developer vocabulary", isOn: $app.settings.developerVocabulary).flowSwitch()
                    }
                }.flowGroup()
            }
            HStack {
                if all.isEmpty {
                    Text(words ? "Your words" : "Your snippets").font(.headline)
                } else {
                    TextField("Search", text: $query).textFieldStyle(.roundedBorder).frame(width: 220)
                }
                Spacer()
                Button {
                    editing = SpokenRule(kind: kind, spoken: "", written: "")
                } label: {
                    Label(words ? "Add word" : "Add snippet", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("n", modifiers: .command)
            }
            if filtered.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(filtered) { rule in
                            HStack(spacing: 12) {
                                Text(rule.spoken).frame(width: 145, alignment: .leading).lineLimit(2)
                                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
                                Text(rule.written).fontWeight(.medium).lineLimit(2).truncationMode(.tail)
                                Spacer()
                                if rule.learned == true {
                                    Text("Learned").font(.caption.weight(.medium)).foregroundStyle(Color.flowAccent)
                                }
                                Button { editing = rule } label: { Image(systemName: "pencil") }
                                    .buttonStyle(.borderless).accessibilityLabel("Edit " + rule.spoken)
                                Button { removing = rule } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless).accessibilityLabel("Delete " + rule.spoken)
                            }.frame(minHeight: 30).padding(.vertical, 8)
                            Divider()
                        }
                    }
                }
            }
            Text("Saved on this Mac. Longer phrases take priority.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .sheet(item: $editing) { draft in
            RuleEditor(settings: $app.settings, rule: draft) { query = "" }
        }
        .alert(words ? "Delete this spelling?" : "Delete this snippet?",
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { target in
            Button("Delete", role: .destructive) { app.settings.rules.removeAll { $0.id == target.id } }
            Button("Cancel", role: .cancel) {}
        } message: { target in Text("“\(target.spoken)” will no longer be replaced.") }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: words ? "character.book.closed" : "text.quote")
                .font(.system(size: 31, weight: .regular)).foregroundStyle(Color.flowAccent)
            if all.isEmpty {
                Text(words ? "Add a spelling you use often" : "Save something you say often")
                    .font(.system(size: 16, weight: .semibold))
                Text(words ? "“Acme labs”    →    Acme Labs" : "“My sign off”    →    Thanks, see you soon!")
                    .foregroundStyle(.secondary).font(.system(size: 14))
            } else {
                Text("No matches").font(.headline)
                Button("Clear search") { query = "" }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.surface.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct RuleEditor: View {
    @Binding var settings: DictationSettings
    @State var rule: SpokenRule
    let didSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var typing: Bool

    private var isWord: Bool { rule.kind == .word }
    private var adding: Bool { !settings.rules.contains { $0.id == rule.id } }
    private var normalized: SpokenRule {
        var clean = rule
        clean.learned = nil
        clean.spoken = clean.spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.written = clean.written.trimmingCharacters(in: .whitespacesAndNewlines)
        if isWord && clean.spoken.isEmpty { clean.spoken = clean.written }
        return clean
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text((adding ? "Add " : "Edit ") + (isWord ? "word" : "snippet")).font(.title2.bold())
            if isWord {
                Text("Correct spelling").font(.headline)
                TextField("Acme Labs", text: $rule.written).focused($typing)
                Text("What the mic hears (optional)").font(.headline)
                TextField("Acme laps", text: $rule.spoken)
                Text("Leave this blank to fix only capitalization.").foregroundStyle(.secondary)
            } else {
                Text("Spoken cue").font(.headline)
                TextField("My sign off", text: $rule.spoken).focused($typing)
                Text("Text to insert").font(.headline)
                TextEditor(text: $rule.written).font(.body).frame(height: 118)
                    .padding(6).background(Color.surface, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(.primary.opacity(0.10)))
            }
            let issue = settings.validationError(for: normalized)
            if let issue, !rule.written.isEmpty { Text(issue).font(.callout).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if let i = settings.rules.firstIndex(where: { $0.id == rule.id }) {
                        settings.rules[i] = normalized
                    } else { settings.rules.append(normalized) }
                    didSave()
                    dismiss()
                }
                .keyboardShortcut(.return, modifiers: isWord ? [] : .command)
                .buttonStyle(.borderedProminent)
                .disabled(issue != nil)
            }
        }
        .textFieldStyle(.roundedBorder).controlSize(.large)
        .padding(24).frame(width: 415)
        .onAppear { typing = true }
    }
}
