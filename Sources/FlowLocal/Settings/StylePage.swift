import SwiftUI

struct StylePage: View {
    @ObservedObject var app: AppController
    @State private var example = "Um, let’s meet Tuesday, actually no, Thursday at three."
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
                SettingRow("Text style") {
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
    }
}
