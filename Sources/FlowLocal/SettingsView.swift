import SwiftUI

struct SettingsView: View {
    @ObservedObject var app: AppController
    private let accent = Color(red: 0.06, green: 0.48, blue: 0.40)

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 62, height: 62)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Flow Local").font(.system(size: 25, weight: .semibold))
                    HStack(spacing: 5) {
                        Image(systemName: "lock.fill").font(.caption)
                        Text("English (Canada) · On this Mac")
                    }
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: app.showSample) {
                    Label("Preview", systemImage: "waveform")
                }
                .help("Show a sample transcript without using your microphone")
                .disabled(app.busy)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Hold to talk").font(.headline)
                    Spacer()
                    Picker("Shortcut", selection: Binding(get: { app.shortcut }, set: app.chooseShortcut)) {
                        ForEach(Shortcut.allCases) { choice in
                            Text(choice.label).tag(choice)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 145)
                    .disabled(app.busy)
                }
                Text(app.shortcutError ?? app.shortcut.hint)
                    .font(.callout)
                    .foregroundStyle(app.shortcutError == nil ? Color.secondary : Color.orange)
                if ParakeetService.bundledModel != nil {
                    HStack {
                        Text("Speech model").font(.headline)
                        Spacer()
                        Picker("Speech model", selection: Binding(get: { app.preferParakeet },
                                                                  set: app.selectParakeet)) {
                            Text("Parakeet v2").tag(true)
                            Text("Apple Speech").tag(false)
                        }
                        .labelsHidden()
                        .frame(width: 145)
                        .disabled(app.busy || app.probing)
                    }
                    if let issue = app.modelIssue {
                        Text(issue).foregroundStyle(.orange)
                        Button("Retry Parakeet", action: app.checkEngine)
                    }
                }
                Divider().padding(.vertical, 4)
                Text("Hold the shortcut while speaking. Release to paste, fix any mistakes where you’re typing, then hold again to continue.")
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)
            }
            .padding(16)
            .background(.background, in: RoundedRectangle(cornerRadius: 15))

            VStack(alignment: .leading, spacing: 14) {
                permission(symbol: "mic.fill", title: "Microphone",
                    detail: "Listens only while you hold the shortcut.",
                    allowed: app.mic == .authorized,
                    button: app.mic == .notDetermined ? "Allow" : "Settings", action: app.requestMic)
                if app.engine == .legacy {
                    Divider()
                    permission(symbol: "waveform", title: "Speech Recognition",
                        detail: "Required for the built-in fallback recognizer.",
                        allowed: app.speech == .authorized,
                        button: app.speech == .notDetermined ? "Allow" : "Settings", action: app.requestSpeech)
                }
                Divider()
                permission(symbol: "text.cursor", title: "Accessibility",
                    detail: "Allows insertion. Editors like Codex use a temporary local clipboard paste.",
                    allowed: app.accessibility, button: "Settings", action: app.requestAccessibility)
                if app.accessibility && app.bound {
                    Divider()
                    HStack(spacing: 12) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 24)
                            .foregroundStyle(.secondary)
                        Text(app.testNextHold
                             ? "Click a field and use your shortcut within 60 seconds to paste “Flow Local test”."
                             : "Try the next hold with sample text and no microphone.")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(app.testNextHold ? "Cancel Test" : "Test Paste", action: app.toggleTest)
                            .disabled(app.busy)
                    }
                }
            }
            .padding(.horizontal, 4)

            Divider()
            HStack(spacing: 8) {
                if app.probing {
                    ProgressView().controlSize(.small)
                    Text("Checking on-device speech…")
                } else if app.engine == nil {
                    Text("No local English model available.")
                    Button("Retry", action: app.checkEngine)
                } else if app.ready {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(app.accessibility ? "Ready in the menu bar" : "Ready in copy-only mode")
                } else {
                    Text(app.bound ? "Allow access above to start dictating." : "Choose an available shortcut.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { NSApp.keyWindow?.close() }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 31)
        .padding(.bottom, 22)
        .frame(width: 464)
        .fixedSize(horizontal: false, vertical: true)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            app.refreshPermissions()
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                if NSApp.isActive && !app.busy { app.refreshPermissions() }
            }
        }
    }

    private func permission(symbol: String, title: String, detail: String, allowed: Bool,
                            button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .frame(width: 24)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if allowed {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.title3)
                    .accessibilityLabel("Allowed")
            } else {
                Button(button, action: action)
            }
        }
    }
}
