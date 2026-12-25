import SwiftUI
import UniformTypeIdentifiers

struct StylePage: View {
    @ObservedObject var app: AppController
    @State private var example = "Um, let’s meet Tuesday, actually no, Thursday at three."
    @State private var editingApps = false
    private var literal: Bool { app.settings.cleanup == .verbatim }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Cleanup on release").font(.headline)
                Picker("Cleanup on release", selection: $app.settings.cleanup) {
                    ForEach(DictationSettings.Cleanup.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(app.settings.cleanup.detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                SettingRow("Default style") {
                    Button("App styles…") { editingApps = true }
                    Picker("Text style", selection: $app.settings.style) {
                        ForEach(DictationSettings.Style.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .frame(width: 155).labelsHidden()
                }
                Divider()
                SettingRow("Line breaks", detail: "Say “new line” or “new paragraph”.") {
                    Toggle("Line breaks", isOn: $app.settings.spokenBreaks).flowSwitch()
                }
                Divider()
                SettingRow("Numbered lists", detail: "Pause after saying “first”, “second” and “third”.") {
                    Toggle("Numbered lists", isOn: $app.settings.numberedLists).flowSwitch()
                }
                Divider()
                SettingRow("Spoken punctuation", detail: "Turn words like “comma” and “period” into punctuation.") {
                    Toggle("Spoken punctuation", isOn: $app.settings.spokenMarks).flowSwitch()
                }
            }.flowGroup().disabled(literal).opacity(literal ? 0.55 : 1)
            VStack(alignment: .leading, spacing: 8) {
                Text("Try a phrase").font(.headline)
                TextField("Type an example to see the result", text: $example)
                    .textFieldStyle(.roundedBorder)
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "arrow.turn.down.right").foregroundStyle(Color.flowAccent)
                    let result = DictationFormatter(app.settings).format(example)
                    Text(result.isEmpty ? "No text to paste" : result)
                        .textSelection(.enabled)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 2)
            }
        }
        .sheet(isPresented: $editingApps) { AppStylesEditor(settings: $app.settings) }
    }
}

struct AppStylesEditor: View {
    @Binding var settings: DictationSettings
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    private var entries: [DictationSettings.AppStyle] {
        (settings.appStyles ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("App styles").font(.title2.bold())
                Spacer()
                Button(action: add) { Label("Add app", systemImage: "plus") }
            }
            Text("Choose a style for each app you add. All other apps use your default style.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if entries.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "textformat").font(.system(size: 30)).foregroundStyle(Color.flowAccent)
                    Text("No app styles yet").font(.headline)
                    Text("Try Casual for Messages to skip the final period.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: 12))
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(entries) { rule in
                            HStack(spacing: 14) {
                                Text(rule.name).lineLimit(1).help(rule.id)
                                Spacer()
                                Picker("Style for " + rule.name, selection: binding(for: rule)) {
                                    ForEach(DictationSettings.Style.allCases, id: \.self) { style in
                                        Text(style.rawValue).tag(style)
                                    }
                                }.frame(width: 128).labelsHidden()
                                Button {
                                    settings.appStyles?.removeAll { $0.id == rule.id }
                                    problem = nil
                                } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).accessibilityLabel("Use default style for " + rule.name)
                            }.padding(.vertical, 12)
                            Divider()
                        }
                    }.flowGroup()
                }
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.orange) }
            HStack {
                Text("Applies to new dictations. Verbatim skips all styles.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 472, height: 376)
    }

    private func binding(for rule: DictationSettings.AppStyle) -> Binding<DictationSettings.Style> {
        Binding(get: { settings.appStyles?.first { $0.id == rule.id }?.style ?? rule.style },
                set: { value in
            if let index = settings.appStyles?.firstIndex(where: { $0.id == rule.id }) {
                settings.appStyles?[index].style = value
            }
        })
    }

    private func add() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.application]
        picker.allowsMultipleSelection = false
        picker.canChooseDirectories = false
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.prompt = "Add"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty else {
            problem = "Choose an installed Mac app with an identifier."
            return
        }
        guard !entries.contains(where: { $0.id == id }) else {
            problem = "That app is already in the list."
            return
        }
        problem = nil
        let name = url.deletingPathExtension().lastPathComponent
        settings.appStyles = entries + [.init(id: id, name: name, style: settings.style)]
    }
}
